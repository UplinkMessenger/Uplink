import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../art/lucide_more.dart';
import '../art/plugin_icon.dart';
import '../claude/assistant.dart';
import '../claude/claude_dm.dart';
import '../claude/claude_network.dart';
import '../inbox/inbox.dart';
import '../inbox/threads.dart';
import '../kit/graphite.dart';
import '../kit/semantic_colors.dart';
import '../kit/settings_type.dart';
import '../l10n/words.dart';
import 'claude_ui.dart';
import 'common.dart';
import 'settings.dart' show SettingsSectionScreen;

/// These are editable openings. The runner supplies the project guide for
/// requests naming Uplink, including ones typed without using this menu.
enum UplinkStarter {
  plugin(pluginIcon),
  feature(Lucide.lightbulb),
  bug(LucideMore.bug),
  sdk(Lucide.code);

  const UplinkStarter(this.icon);
  final LucideIcon icon;

  String get label => switch (this) {
    plugin => 'Make a plugin'.t,
    feature => 'Add a feature'.t,
    bug => 'Fix a bug'.t,
    sdk => 'Use the SDK'.t,
  };

  String get opening => switch (this) {
    plugin => "I'd like to build an Uplink plugin that".t,
    feature => "I'd like to build a new feature in Uplink".t,
    bug => 'Fix this Uplink bug'.t,
    sdk => "I'd like to use the Uplink SDK to".t,
  };

  static String get hint => 'Includes repository locations, build steps and pull request guidance.'.t;

  static void choose(BuildContext chip, ValueChanged<UplinkStarter> start) {
    final box = chip.tokens.desktopMenus ? null : chip.findRenderObject();
    final rtl = Directionality.of(chip) == TextDirection.rtl;
    final at = box is RenderBox && box.hasSize ? box.localToGlobal(Offset(rtl ? 0 : box.size.width, -5)) : null;
    showChoices(
      chip,
      anchor: RightClick.inOverlay(chip, at),
      anchorRight: !rtl,
      title: hint,
      choices: [for (final starter in values) Choice(starter.label, starter.icon, () => start(starter))],
    );
  }
}

enum TaskLayout {
  focus(Lucide.locateFixed),
  timeline(Lucide.gitBranch),
  board(Lucide.squareKanban),
  terminal(Lucide.terminal);

  const TaskLayout(this.icon);
  final LucideIcon icon;

  String get label => switch (this) {
    focus => '${'Focus'.t} + ${'Inbox'.t}',
    timeline => 'Timeline'.t,
    board => 'Board'.t,
    terminal => 'Terminal'.t,
  };

  String get hint => switch (this) {
    focus => 'Questions first, then tasks with reply previews'.t,
    timeline => 'Latest updates grouped by day'.t,
    board => 'Separate lanes for questions, work and results'.t,
    terminal => 'Compact log with commands and costs'.t,
  };

  static TaskLayout of(ClaudeNetwork n) => values.where((l) => l.name == n.layout).firstOrNull ?? focus;
  static void choose(BuildContext context, ClaudeNetwork n) => showChoices(
    context,
    title: 'Task layout'.t,
    choices: [for (final layout in values) Choice(layout.label, layout == of(n) ? Lucide.check : layout.icon, () => n.layout = layout.name, hint: layout.hint, selected: layout == of(n))],
  );
}

/// Both plugins use the normal inbox composer and thread panel. Only the list
/// of roots is laid out here. All views act on the same underlying task.
class AssistantTasks extends StatelessWidget {
  const AssistantTasks({super.key, required this.network, required this.threads, required this.open, required this.menu, required this.start, this.selected});
  final ClaudeNetwork network;
  final InboxThreads threads;
  final void Function(InboxMessage) open, menu;
  final ValueChanged<UplinkStarter> start;
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final layout = TaskLayout.of(network);
    final filter = network.filterIn(network.id);
    final tasks = threads.timeline.reversed.toList();
    DateTime updated(InboxMessage m) {
      final last = threads.repliesOf(m.id).lastOrNull?.date ?? m.date;
      final at = network.dm.stateOf(m.id).at;
      return at > last.millisecondsSinceEpoch ? DateTime.fromMillisecondsSinceEpoch(at) : last;
    }

    if (layout == TaskLayout.timeline) tasks.sort((a, b) => updated(b).compareTo(updated(a)));
    final terminal = layout == TaskLayout.terminal;
    final key = ValueKey((network.id, layout, filter));
    final ink = t.color('app-ink');
    final accent = switch (network.assistant) {
      Assistant.local => t.isDark ? const Color(0xFF34C48A) : const Color(0xFF168364),
      Assistant.codex => t.isDark ? t.hueSwatch('blue') : const Color(0xFF235CC6),
      Assistant.claude => t.isDark ? t.hueSwatch('coral') : const Color(0xFFA44827),
    };
    final rule = ink.withValues(alpha: .11);
    Widget tile(InboxMessage m, {bool featured = false}) => _Task(
      key: ValueKey('task-${m.id}'),
      network: network,
      layout: layout,
      message: m,
      replies: threads.repliesOf(m.id),
      onOpen: () => open(m),
      menu: () => menu(m),
      selected: selected == m.id,
      featured: featured,
      updated: updated(m),
    );

    Widget list() {
      if (tasks.isEmpty) {
        if (filter != 'all') {
          return Center(
            child: Text('Nothing here'.t, style: pageText(t, 14, color: t.color('app-ink-2'))),
          );
        }
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClaudeMark(size: 42, assistant: network.assistant, color: network.assistant.isLocal ? accent : null),
                const SizedBox(height: 18),
                Text(
                  network.assistant.isLocal ? 'Ask a local model'.t : network.assistant.isCodex ? 'Give Codex a task'.t : 'Give Claude a task'.t,
                  textAlign: TextAlign.center,
                  style: pageText(t, 22, weight: 'semibold', tracking: -.6),
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 330),
                  child: Text(
                    network.assistant.isLocal ? 'Choose a model below. Each message starts a thread. Reply in that thread to keep the conversation going.'.t : network.dm.ready
                        ? 'Describe a change or attach a file. Each task starts a thread where you can follow the work.'.t
                        : network.assistant.isCodex
                        ? 'Open Uplink on your computer and add an OpenAI API key in Settings › Codex. Replies appear on every device.'.t
                        : 'Tasks run on a computer of yours with Uplink open, an Anthropic API key added in its Settings › Claude, and Run tasks on this computer on. Write them here; the answers come back to every device.'
                              .t,
                    textAlign: TextAlign.center,
                    style: pageText(t, 14, color: t.color('app-ink-2'), height: 1.5),
                  ),
                ),
                if (!network.assistant.isLocal && !network.dm.ready && ClaudeNetwork.canRun)
                  GlacierPressable(
                    onPressed: () => push<void>(context, (_) => SettingsSectionScreen(network.id)),
                    builder: (_, state) => Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        'Open settings'.t,
                        style: pageText(t, 14, weight: 'semibold', color: accent).copyWith(decoration: state.hovered ? TextDecoration.underline : null),
                      ),
                    ),
                  ),
                const SizedBox(height: 20),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 408),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final starter in UplinkStarter.values)
                        GlacierPressable(
                          key: ValueKey('starter-${starter.name}'),
                          semanticLabel: starter.label,
                          onPressed: () => start(starter),
                          builder: (_, state) => Container(
                            margin: const EdgeInsets.symmetric(vertical: 3),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            constraints: const BoxConstraints(minHeight: 48),
                            decoration: BoxDecoration(
                              color: t.color(state.hovered || state.focused || state.pressed ? 'app-paper-3' : 'app-paper-2'),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                AppIcon(starter.icon, size: 18, color: accent),
                                const SizedBox(width: 12),
                                Expanded(child: Text('${starter.opening}…', style: pageText(t, 14, weight: 'medium', height: 1.35))),
                                const SizedBox(width: 8),
                                AppIcon(Lucide.arrowRight, size: 15, color: t.color('app-ink-3')),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      Text(UplinkStarter.hint, textAlign: TextAlign.center, style: pageText(t, 12, color: t.color('app-ink-2'), height: 1.4)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      }
      if (layout == TaskLayout.board) {
        final groups = <String, List<InboxMessage>>{'Needs you'.t: [], 'Working'.t: [], 'Done'.t: []};
        for (final m in tasks) {
          final state = network.dm.stateOf(m.id).status;
          groups[state == ClaudeTaskStatus.asking
                  ? 'Needs you'.t
                  : state.open
                  ? 'Working'.t
                  : 'Done'.t]!
              .add(m);
        }
        final lanes = groups.entries.where((e) => e.value.isNotEmpty).toList();
        return LayoutBuilder(
          builder: (context, bounds) {
            final wide = bounds.maxWidth >= 760 && lanes.length > 1;
            Widget lane(MapEntry<String, List<InboxMessage>> group) {
              final color = _tone(t, network.dm.stateOf(group.value.first.id).status);
              return Container(
                margin: const EdgeInsets.all(5),
                padding: const EdgeInsets.fromLTRB(9, 0, 9, 9),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: t.isDark ? .095 : .065),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 13),
                      child: Row(
                        children: [
                          _dot(color),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(group.key, style: pageText(t, 14, weight: 'semibold')),
                          ),
                          Text(
                            '${group.value.length}',
                            style: pageText(t, 12, weight: 'semibold', color: color),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: ListView.separated(
                        padding: EdgeInsets.zero,
                        primary: false,
                        shrinkWrap: !wide,
                        physics: wide ? null : const NeverScrollableScrollPhysics(),
                        itemCount: group.value.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (_, i) => tile(group.value[i]),
                      ),
                    ),
                  ],
                ),
              );
            }

            if (wide) {
              return Padding(
                padding: const EdgeInsets.all(9),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [for (final group in lanes) Expanded(child: lane(group))],
                ),
              );
            }
            return ListView(padding: const EdgeInsets.all(8), children: lanes.map(lane).toList());
          },
        );
      }
      // Pin one actionable task. The remaining inbox stays newest first,
      // including when a question is answered or the current task finishes.
      InboxMessage? featured;
      if (layout == TaskLayout.focus && filter != 'archived') {
        InboxMessage? firstWith(ClaudeTaskStatus status) => tasks.where((m) => network.dm.stateOf(m.id).status == status).firstOrNull;
        featured = firstWith(ClaudeTaskStatus.asking) ?? firstWith(ClaudeTaskStatus.running) ?? firstWith(ClaudeTaskStatus.waiting);
        if (featured != null && featured != tasks.first) {
          tasks
            ..remove(featured)
            ..insert(0, featured);
        }
      }
      return ListView.builder(
        padding: EdgeInsets.symmetric(horizontal: layout == TaskLayout.timeline ? 16 : 0, vertical: terminal ? 0 : 10),
        itemCount: tasks.length,
        itemBuilder: (context, i) {
          final m = tasks[i];
          final day = dayHeading(updated(m));
          final timeline = layout == TaskLayout.timeline;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (timeline && (i == 0 || dayHeading(updated(tasks[i - 1])) != day))
                Padding(
                  padding: const EdgeInsets.fromLTRB(1, 8, 0, 12),
                  child: Text(day.t, style: pageText(t, 19, tracking: -.45, weight: 'semibold')),
                ),
              if (featured != null && i == 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
                  child: Text(
                    'Other tasks'.t,
                    style: pageText(t, 14, weight: 'semibold', color: t.color('app-ink-2')),
                  ),
                ),
              if (terminal && i == 0)
                Container(
                  color: const Color(0xFF1D272D),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    children: [
                      AppIcon(Lucide.terminal, size: 16, color: const Color(0xFF73E4BF)),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text('uplink / ${network.id}', style: pageText(t, 12, mono: true, color: const Color(0xFFE6EDF0))),
                      ),
                      Text('${'Tasks'.t} · ${tasks.length}', style: pageText(t, 12, mono: true, color: const Color(0xFFABC1CB))),
                    ],
                  ),
                ),
              if (m == featured)
                Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: tile(m, featured: true))
              else
                tile(m),
            ],
          );
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: rule)),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                for (final f in network.filtersIn(network.id))
                  GlacierPressable(
                    key: ValueKey('filter-${f.id}'),
                    selected: f.id == filter,
                    onPressed: () => network.setFilterIn(network.id, f.id),
                    builder: (_, state) {
                      final active = f.id == filter;
                      final color = active
                          ? accent
                          : state.hovered || state.focused
                          ? ink
                          : t.color('app-ink-2');
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        padding: const EdgeInsets.symmetric(horizontal: 9),
                        constraints: const BoxConstraints(minHeight: 44),
                        decoration: BoxDecoration(
                          border: Border(bottom: BorderSide(width: 2, color: active ? accent : const Color(0x00000000))),
                        ),
                        child: Row(
                          children: [
                            Text(
                              f.label,
                              style: pageText(t, 13, weight: active ? 'semibold' : 'medium', color: color),
                            ),
                            if (f.count > 0) ...[
                              const SizedBox(width: 5),
                              DecoratedBox(
                                decoration: BoxDecoration(color: color.withValues(alpha: .10), borderRadius: BorderRadius.circular(6)),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                  child: Text(
                                    '${f.count}',
                                    style: pageText(t, 11, color: color, weight: 'semibold'),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: ColoredBox(
            key: key,
            color: terminal && tasks.isNotEmpty ? const Color(0xFF11191E) : t.color('app-paper'),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: switch (layout) {
                  TaskLayout.focus => double.infinity,
                  TaskLayout.board => 1350,
                  _ => 900,
                }),
                child: list(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

Color _tone(Tokens t, ClaudeTaskStatus status, {bool terminal = false}) {
  final dark = t.isDark || terminal;
  return switch (status) {
    ClaudeTaskStatus.asking => dark ? const Color(0xFFFFC165) : const Color(0xFF945504),
    ClaudeTaskStatus.running => dark ? const Color(0xFF85BBFF) : const Color(0xFF255FC3),
    ClaudeTaskStatus.done => dark ? const Color(0xFF69D7AD) : const Color(0xFF087452),
    ClaudeTaskStatus.failed => dark ? const Color(0xFFFF928E) : const Color(0xFFB53331),
    _ => dark ? const Color(0xFFB1BFC9) : const Color(0xFF586273),
  };
}

LucideIcon _symbol(ClaudeTaskStatus status) => switch (status) {
  ClaudeTaskStatus.asking => Lucide.messageCircleQuestionMark,
  ClaudeTaskStatus.running => Lucide.activity,
  ClaudeTaskStatus.done => Lucide.circleCheck,
  ClaudeTaskStatus.failed => Lucide.circleAlert,
  ClaudeTaskStatus.waiting => Lucide.clock,
  ClaudeTaskStatus.stopped => Lucide.circleStop,
};

Widget _dot(Color color) => Container(
  width: 8,
  height: 8,
  decoration: BoxDecoration(shape: BoxShape.circle, color: color),
);

class _Task extends StatelessWidget {
  const _Task({
    super.key,
    required this.network,
    required this.layout,
    required this.message,
    required this.replies,
    required this.onOpen,
    required this.menu,
    required this.featured,
    required this.selected,
    required this.updated,
  });
  final ClaudeNetwork network;
  final TaskLayout layout;
  final InboxMessage message;
  final DateTime updated;
  final List<InboxMessage> replies;
  final VoidCallback onOpen, menu;
  final bool featured, selected;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final state = network.dm.stateOf(message.id);
    final status = state.status;
    final card = message.cards.firstOrNull;
    final action = card?.buttons.firstOrNull;
    final timeline = layout == TaskLayout.timeline, board = layout == TaskLayout.board, terminal = layout == TaskLayout.terminal;
    final inboxRow = layout == TaskLayout.focus && !featured;
    final ink = terminal ? const Color(0xFFE7F0F3) : t.color('app-ink');
    final muted = terminal ? const Color(0xFFA3B8C2) : t.color('app-ink-2');
    final subtle = terminal ? const Color(0xFF99ADB9) : t.color('app-ink-3');
    final color = _tone(t, status, terminal: terminal);
    final edge = ink.withValues(alpha: .11);
    final prompt = message.text.trim().isEmpty ? message.media.firstOrNull?.name ?? 'Attachment'.t : message.text.trim();
    final last = replies.lastOrNull;
    final preview = status == ClaudeTaskStatus.running && state.doing.isNotEmpty
        ? state.doing
        : last?.text.trim().isNotEmpty == true
        ? last!.text.trim()
        : last?.media.firstOrNull?.name ?? '';
    final title = card?.title ?? message.sender;
    TextStyle style(double size, {Color? fg, bool bold = false, double tracking = 0}) =>
        pageText(t, size, weight: bold ? 'semibold' : 'regular', color: fg ?? ink, height: 1.35, tracking: tracking, mono: terminal);

    Widget button() => action == null
        ? const SizedBox.shrink()
        : GlacierPressable(
            key: ValueKey('task-action-${message.id}'),
            onPressed: () => network.act(action.url),
            builder: (_, press) {
              final c = status.open ? (terminal || t.isDark ? const Color(0xFFFF9F98) : const Color(0xFFB63936)) : muted;
              return Container(
                constraints: const BoxConstraints(minHeight: 36),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                decoration: BoxDecoration(
                  color: c.withValues(
                    alpha: press.hovered || press.focused
                        ? .17
                        : status.open
                        ? .08
                        : .055,
                  ),
                  borderRadius: BorderRadius.circular(terminal ? 4 : 9),
                ),
                child: Text(action.text, style: style(12, fg: c, bold: true)),
              );
            },
          );
    Widget details() => Row(
      children: [
        if (replies.isNotEmpty) ...[
          AppIcon(Lucide.messageSquare, size: 14, color: subtle),
          const SizedBox(width: 4),
          Text('${replies.length}', style: style(12, fg: muted)),
          const SizedBox(width: 12),
        ],
        if (message.media.isNotEmpty) ...[
          AppIcon(Lucide.file, size: 14, color: subtle),
          const SizedBox(width: 4),
          Text('${message.media.length}', style: style(12, fg: muted)),
          const SizedBox(width: 10),
        ],
        if (state.runner.isNotEmpty && !terminal) ...[AppIcon(Lucide.laptop, size: 14, color: subtle), const SizedBox(width: 5)],
        Expanded(
          child: Text(
            state.runner,
            style: style(12, fg: muted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 6),
        button(),
      ],
    );
    Widget statusLine() => Row(
      children: [
        if (board || featured) ...[AppIcon(_symbol(status), size: 15, color: color), const SizedBox(width: 6)],
        Expanded(
          child: Text(title, style: style(12, fg: color, bold: true)),
        ),
        const SizedBox(width: 6),
        Text(listWhen(message.date), style: style(12, fg: muted)),
      ],
    );

    Widget logLine() => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('>', style: style(15, fg: const Color(0xFF73E4BF), bold: true)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(prompt, style: style(14, bold: true), maxLines: 2, overflow: TextOverflow.ellipsis),
              if (preview.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  preview,
                  style: style(12, fg: muted),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              const SizedBox(height: 6),
              Text('[${listWhen(updated)}] $title', style: style(12, fg: color)),
            ],
          ),
        ),
        const SizedBox(width: 6),
        button(),
      ],
    );
    Widget event() => Stack(
      children: [
        PositionedDirectional(start: 80, top: 0, bottom: 0, width: 2, child: ColoredBox(color: edge)),
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 18),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 68,
                child: Text(clock(updated), style: style(12, fg: muted, bold: true)),
              ),
              Container(
                width: 12,
                height: 12,
                margin: const EdgeInsets.fromLTRB(7, 2, 16, 0),
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(color: t.color('app-paper'), width: 2),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(title, style: style(12, fg: color, bold: true)),
                    const SizedBox(height: 5),
                    Text(prompt, style: style(17, bold: true, tracking: -.35), maxLines: 3, overflow: TextOverflow.ellipsis),
                    if (preview.isNotEmpty) ...[
                      const SizedBox(height: 9),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                        decoration: BoxDecoration(color: color.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)),
                        child: Text(preview, maxLines: 4, overflow: TextOverflow.ellipsis, style: style(14)),
                      ),
                    ],
                    const SizedBox(height: 7),
                    details(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
    Widget body() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        statusLine(),
        SizedBox(
          height: featured
              ? 15
              : inboxRow
              ? 3
              : 6,
        ),
        Text(
          prompt,
          maxLines: featured
              ? 5
              : inboxRow
              ? 2
              : 3,
          overflow: TextOverflow.ellipsis,
          style: style(
            featured
                ? 24
                : inboxRow
                ? 15
                : 16,
            bold: true,
            tracking: featured ? -.75 : -.25,
          ),
        ),
        if (preview.isNotEmpty) ...[
          SizedBox(
            height: featured
                ? 13
                : inboxRow
                ? 3
                : 5,
          ),
          Text(
            preview,
            maxLines: featured
                ? 8
                : board
                ? 4
                : 2,
            overflow: TextOverflow.ellipsis,
            style: style(featured ? 15 : 14, fg: muted),
          ),
        ],
        SizedBox(
          height: featured
              ? 14
              : inboxRow
              ? 3
              : 10,
        ),
        details(),
        if (featured) ...[
          const SizedBox(height: 14),
          Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(12)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    status == ClaudeTaskStatus.asking ? 'Answer in thread'.t : 'Open thread'.t,
                    textAlign: TextAlign.center,
                    style: style(14, fg: t.color('app-paper'), bold: true),
                  ),
                ),
                const SizedBox(width: 8),
                AppIcon(Directionality.of(context) == TextDirection.rtl ? Lucide.arrowLeft : Lucide.arrowRight, size: 16, color: t.color('app-paper')),
              ],
            ),
          ),
        ],
      ],
    );

    Widget marker() => Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: Color.alphaBlend(color.withValues(alpha: .11), t.color('app-paper')), borderRadius: BorderRadius.circular(11)),
      child: AppIcon(_symbol(status), size: 18, color: color),
    );

    return GlacierPressable(
      onPressed: onOpen,
      onLongPress: menu,
      selected: selected,
      builder: (_, press) {
        final active = selected || press.hovered || press.focused;
        final raised = featured || board;
        final fill = Color.alphaBlend(color.withValues(alpha: active ? .095 : 0), terminal ? const Color(0xFF11191E) : t.color('app-paper'));
        final radius = BorderRadius.circular(
          featured
              ? 22
              : board
              ? 12
              : 0,
        );
        return AnimatedContainer(
          // A completed task switches from a rounded card to an inbox divider.
          // Flutter cannot interpolate between those two border shapes.
          key: ValueKey(raised),
          duration: const Duration(milliseconds: 130),
          padding: EdgeInsets.all(
            featured
                ? 21
                : board
                ? 13
                : 0,
          ),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: radius,
            gradient: featured
                ? LinearGradient(
                    begin: AlignmentDirectional.topStart,
                    end: AlignmentDirectional.bottomEnd,
                    colors: [Color.alphaBlend(color.withValues(alpha: .16), fill), Color.alphaBlend(color.withValues(alpha: .035), fill)],
                  )
                : null,
            border: raised
                ? Border.all(color: featured || active ? color.withValues(alpha: .35) : edge)
                : timeline
                ? null
                : Border(bottom: BorderSide(color: edge)),
          ),
          child: raised
              ? body()
              : timeline
              ? event()
              : terminal
              ? Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), child: logLine())
              : Padding(
                  padding: const EdgeInsets.fromLTRB(16, 13, 16, 9),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      marker(),
                      const SizedBox(width: 13),
                      Expanded(child: body()),
                    ],
                  ),
                ),
        );
      },
    );
  }
}
