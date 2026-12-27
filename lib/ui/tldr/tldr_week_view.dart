// The digest of a week: each chat in turn, narrowed by kind or by app, opened from the dashboard.
// Part of lib/ui/tldr/tldr_dashboard.dart. The reading is done by lib/tldr/tldr_week.dart.
part of 'tldr_dashboard.dart';

enum _WeekFilter { all, direct, groups }

/// The digest shares the dashboard's scan. Filtering and opening sources only
/// change the view, never the scan or the conversations' read state.
class _WeekView extends StatefulWidget {
  const _WeekView({required this.week, required this.back, required this.open, this.page = false});
  final TldrWeek week;

  /// A page of its own, with the way back where a page has it.
  final bool page;
  final VoidCallback back;
  final ValueChanged<TldrCard> open;

  @override
  State<_WeekView> createState() => _WeekViewState();
}

class _WeekViewState extends State<_WeekView> {
  TldrWeek get week => widget.week;
  _WeekFilter kind = _WeekFilter.all;
  String? source;
  WeekChat? expanded;
  WeekBatch? messages;
  bool progressOpen = false;
  bool showGaps = false;

  void _select(WeekChat? chat) {
    expanded = chat;
    messages = null;
  }

  core.DashboardWeek get _view => core.dashboardWeek(
    chats: [for (final row in week.chats) (source: row.source, direct: row.card.kind == TldrKind.dm)],
    source: source,
    direct: switch (kind) { _WeekFilter.all => null, _WeekFilter.direct => true, _WeekFilter.groups => false },
  );

  void _filterApps(BuildContext context) {
    void apply(String? next) => setState(() {
      source = next;
      _select(null);
    });

    final names = _view.apps;
    showChoices(context, choices: [
      Choice('All apps'.t, Lucide.listFilter, () => apply(null), selected: source == null),
      for (final name in names)
        Choice(name, Lucide.messageSquare, () => apply(name), selected: name == source),
    ]);
  }

  void _retry() {
    setState(() {
      progressOpen = showGaps = false;
      if (!week.running) {
        _select(null);
        kind = _WeekFilter.all;
        source = null;
      }
    });
    if (week.running) {
      week.stop();
    } else {
      unawaited(week.scan(refresh: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return LayoutBuilder(builder: (context, box) {
      final compact = box.maxWidth < 500;
      final pad = compact ? 14.0 : 24.0;
      return ListenableBuilder(listenable: week, builder: (context, _) {
        final enabled = Summaries.chosen(week.app);
        final rows = [for (final i in _view.rows) week.chats[i]];
        final title = Text('Weekly catch-up'.t,
          style: pageText(t, t.lenOf(compact ? '1.125rem' : '1.25rem'), weight: 'bold', color: t.color('app-ink'), tracking: -.6));
        final dates = Text(shortDateRange(week.from, week.until),
          style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')));
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(widget.page ? pad - 12 : pad, compact ? 12 : 18, widget.page ? pad : pad - 8, 10),
            child: Row(children: [
              if (widget.page)
                IconTap(key: const ValueKey('week-back'), icon: Lucide.arrowLeft, label: 'Back', size: 22, onPressed: widget.back),
              Expanded(child: Semantics(header: true, child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 3,
                children: [title, dates],
              ))),
              if (enabled) ...[
                const SizedBox(width: 6),
                ListenableBuilder(
                  listenable: SummaryPacer.instance.activity,
                  builder: (context, _) => _progress(context, compact),
                ),
              ],
              if (!widget.page)
                IconTap(key: const ValueKey('week-back'), icon: Lucide.x, box: 40, size: 19,
                  label: 'Close'.t, onPressed: widget.back),
            ]),
          ),
          if (enabled) _filters(context, compact, pad),
          Expanded(child: enabled && rows.isEmpty && week.collecting
              ? BonedList(
                  count: 8,
                  fill: true,
                  label: 'Reading history…',
                  padding: EdgeInsets.symmetric(horizontal: pad),
                  row: (context, i) => _conversation(context, WeekChat(_standIn(i), boneWords(8, i), ''), compact, i == 0),
                )
              : !enabled || rows.isEmpty
              ? Center(child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: pad),
                  child: Text(!enabled
                    ? 'Turn on summaries in Settings → Messages → Summaries.'.t
                    : 'No messages found for this selection.'.t,
                    textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
                ))
              : _list(rows, compact, pad)),
        ]);
      });
    });
  }

  Widget _filters(BuildContext context, bool compact, double pad) {
    final t = context.tokens;
    final accent = _accent(t, TldrKind.circle);
    Widget tab(_WeekFilter filter, String label) {
      final selected = filter == kind;
      return GlacierPressable(
        key: ValueKey('week-filter-${filter.name}'),
        selected: selected,
        onPressed: () => setState(() {
          kind = filter;
          _select(null);
        }),
        builder: (context, state) => Container(
          constraints: const BoxConstraints(minHeight: 44),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: state.focused ? accent.withValues(alpha: .12) : null,
            border: Border(bottom: BorderSide(width: 2, color: selected ? accent : const Color(0x00000000))),
          ),
          child: Text(label, style: pageText(t, t.fontSize(compact ? 'xs' : 'sm'),
            weight: selected ? 'semibold' : 'medium', color: t.color(selected ? 'app-ink' : 'app-ink-3'))),
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: t.color('app-rule')))),
      child: Padding(
        padding: EdgeInsetsDirectional.only(start: pad, end: pad - 8),
        child: Row(children: [
          Expanded(child: SingleChildScrollView(
            primary: false,
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              tab(_WeekFilter.all, 'All'.t),
              SizedBox(width: compact ? 14 : 22),
              tab(_WeekFilter.direct, compact ? 'Direct'.t : 'Direct messages'.t),
              SizedBox(width: compact ? 14 : 22),
              tab(_WeekFilter.groups, 'Groups'.t),
            ]),
          )),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: compact ? 110 : 190),
            child: Builder(builder: (anchor) => _Action(
              key: const ValueKey('week-apps'), icon: Lucide.listFilter, words: source ?? 'All apps'.t,
              color: source == null ? null : accent, onPressed: () => _filterApps(anchor),
            )),
          ),
        ]),
      ),
    );
  }

  /// The percent always describes the full scan, even with a filter selected.
  Widget _progress(BuildContext context, bool compact) {
    final t = context.tokens;
    final accent = _accent(t, TldrKind.circle);
    final progress = core.tileWeek(
      collecting: week.collecting, total: week.total, done: week.summarized, gaps: week.gaps.isNotEmpty,
      failure: Qwen.instance.summaryFailure != null, unavailable: week.unavailable,
    );
    final share = progress.share;
    final percent = progress.percent == null ? null : '${progress.percent}%';
    final issue = progress.issue;
    final activity = SummaryPacer.instance.activity.value;
    final label = week.running && activity.waitingForCpu ? 'Waiting for lower CPU use'.t
        : week.collecting ? 'Reading history…'.t
        : week.running ? 'Summarizing'.t
        : week.stopped ? 'Stopped'.t : 'Progress'.t;
    final status = [label, ?percent].join('  ');
    return GlacierPopover(
      placement: Placement.bottomEnd,
      showArrow: false,
      open: progressOpen,
      onOpenChange: (open) => setState(() {
        progressOpen = open;
        if (!open) showGaps = false;
      }),
      minWidth: 0,
      maxWidth: math.min(348, MediaQuery.sizeOf(context).width - 24),
      padding: EdgeInsets.zero,
      ariaLabel: 'Summary progress'.t,
      trigger: (context, trigger) => GlacierPressable(
        key: const ValueKey('week-progress'),
        semanticLabel: '${'Summary progress'.t} · $status',
        onPressed: trigger.toggle,
        builder: (context, state) {
          final hot = state.focused || state.pressed || progressOpen;
          if (week.running) {
            return SizedBox(width: compact ? 82 : 166, child: TldrSummingCard(
              words: compact ? percent ?? '…' : label,
              count: compact ? null : percent,
              share: share,
              highlighted: hot,
            ));
          }
          final ink = issue ? _accent(t, TldrKind.chat) : accent;
          return Container(
            constraints: BoxConstraints(minHeight: 36, maxWidth: compact ? 96 : 180),
            decoration: BoxDecoration(color: ink.withValues(alpha: hot ? .17 : .09), borderRadius: BorderRadius.circular(8)),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              AppIcon(issue ? Lucide.circleAlert : Lucide.brain, size: 16, color: ink, wash: false),
              const SizedBox(width: 6),
              Flexible(child: Text(compact ? percent ?? label : status, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: ink))),
            ]),
          );
        },
      ),
      child: _progressPanel(context, progress),
    );
  }

  Widget _progressPanel(BuildContext context, core.TileWeek progress) {
    final total = progress.total, done = progress.done, share = progress.share;
    final t = context.tokens;
    final muted = pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'));
    final accent = _accent(t, TldrKind.circle);
    final warning = _accent(t, TldrKind.chat);
    return SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.all(16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Summary progress'.t, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink'))),
        const SizedBox(height: 8),
        Text(week.collecting
          ? 'Reading history · {n} conversations checked'.tf({'n': week.checked})
          : '{done} of {all} messages summarized · {n} conversations'.tf({'done': done, 'all': total, 'n': week.chats.length}),
          style: muted.copyWith(color: t.color('app-ink-2'))),
        if (total > 0) ...[
          const SizedBox(height: 8),
          Container(height: 4, alignment: AlignmentDirectional.centerStart, color: t.color('app-rule'),
            child: FractionallySizedBox(widthFactor: share, child: ColoredBox(color: accent, child: const SizedBox.expand()))),
        ],
        const SizedBox(height: 10),
        if (week.running && week.current.isNotEmpty)
          Text(ownWords(week.current), maxLines: 3, overflow: TextOverflow.ellipsis, style: muted),
        if (week.stopped) Text('Stopped. Resummarize to check the full week.'.t, style: muted),
        if (Qwen.instance.summaryFailure case final failure?)
          Text(failure.t, style: muted.copyWith(color: warning))
        else if (progress.unavailable)
          Text('Local AI is unavailable. Matching desktop summaries and source messages are shown.'.t, style: muted),
        if (week.gaps.isNotEmpty) ...[
          _Action(icon: Lucide.circleAlert, words: 'Incomplete history · {n} sources'.tf({'n': week.gaps.length}),
            color: warning, onPressed: () => setState(() => showGaps = !showGaps)),
          if (showGaps) ...[
            Text('Some sources could not return their full history. Resummarize to retry.'.t, style: muted),
            for (final gap in week.gaps) Text(ownWords(gap), style: muted),
          ],
        ],
        const SizedBox(height: 8),
        Row(children: [
          if (week.model.isNotEmpty)
            Expanded(child: Row(key: const ValueKey('week-model'), children: [
              AppIcon(Lucide.brain, size: 16, color: accent, wash: false),
              const SizedBox(width: 6),
              Flexible(child: Text(week.model, style: muted)),
            ]))
          else const Spacer(),
          Flexible(child: _Action(
            key: const ValueKey('week-retry'), icon: week.running ? Lucide.square : Lucide.refreshCw,
            words: week.running ? 'Stop'.t : 'Resummarize'.t, color: accent, onPressed: _retry,
          )),
        ]),
      ]),
    );
  }

  /// Interleave the expanded conversation's batches with the other headers.
  /// A long thread still builds only visible batches and one set of sources.
  Widget _list(List<WeekChat> rows, bool compact, double pad) {
    final selected = expanded;
    final index = selected == null ? -1 : rows.indexOf(selected);
    final parts = index < 0 ? 0 : rows[index].batches.length;
    return ListView.builder(
      key: ValueKey(('week-list', kind, source)),
      primary: false,
      padding: EdgeInsets.symmetric(horizontal: pad),
      itemCount: rows.length + parts,
      itemBuilder: (context, i) {
        if (i > index && i <= index + parts) {
          final chat = rows[index];
          return _part(context, chat, chat.batches[parts - (i - index)], compact);
        }
        final row = i > index ? i - parts : i;
        final chat = rows[row];
        return _conversation(context, chat, compact, row == 0);
      },
    );
  }

  String _fallback(WeekBatch batch) => batch.attempted
      ? 'No AI summary for these messages.'.t
      : week.running ? 'Waiting for summary…'.t : 'Not summarized'.t;

  Widget _conversation(BuildContext context, WeekChat chat, bool compact, bool first) {
    final t = context.tokens;
    final card = chat.card;
    final open = expanded == chat;
    final muted = pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'));
    final batch = core.windowLast([for (final b in chat.batches) b.summary != null]);
    final preview = batch == null ? null : chat.batches[batch];
    final workspace = card.circle?.name ?? card.where;
    final title = workspace == null ? card.title : '$workspace · ${card.title}';
    final details = [
      chat.source,
      if (open && workspace == null && chat.location.isNotEmpty) ownWords(chat.location),
      if (core.tilePartial(chat.summarized, card.count))
        '{done} of {n} summarized'.tf({'done': chat.summarized, 'n': card.count})
      else _messages(card.count),
      if (!open && preview == null) _fallback(chat.batches.last),
    ].join(' · ');
    return DecoratedBox(
      decoration: BoxDecoration(border: first ? null : Border(top: BorderSide(color: t.color('app-rule')))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          expanded: open,
          child: GlacierPressable(
            key: ValueKey('week-row-${card.key}'),
            onPressed: () => setState(() => _select(open ? null : chat)),
            builder: (context, state) => Container(
              padding: EdgeInsets.only(top: compact ? 13 : 16, bottom: open ? 0 : compact ? 13 : 16),
              color: state.focused || state.pressed ? t.color('app-paper-2') : null,
              child: Row(crossAxisAlignment: open ? CrossAxisAlignment.center : CrossAxisAlignment.start, children: [
                if (card.opens is Conversation)
                  Avatar(
                    people: card.people, size: compact ? 32 : 38,
                    badge: AppIcon(chat.source == 'Uplink' ? Lucide.messageSquare : Lucide.smartphone,
                      size: 13, wash: false, color: t.color('app-ink-2')),
                  )
                else
                  _Face(card: card, size: compact ? 32 : 38),
                SizedBox(width: compact ? 11 : 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(ownWords(title), maxLines: open ? null : 1,
                      overflow: open ? null : TextOverflow.ellipsis,
                      style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink')))),
                    const SizedBox(width: 8),
                    Text(listWhen(card.last, week.until), style: muted),
                    const SizedBox(width: 6),
                    AppIcon(open ? Lucide.chevronUp : Lucide.chevronDown, size: 15, color: t.color('app-ink-3'), wash: false),
                  ]),
                  if (!open) ...[
                    const SizedBox(height: 4),
                    if (preview == null)
                      Text(details, style: muted)
                    else
                      Text(ownWords(preview.summary!), key: ValueKey('week-preview-${card.key}'),
                        maxLines: compact ? 3 : 2, overflow: TextOverflow.ellipsis,
                        style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.45)),
                  ],
                ])),
              ]),
            ),
          ),
        ),
        if (open)
          Padding(
            padding: EdgeInsetsDirectional.only(start: compact ? 0 : 52, bottom: 6),
            child: Row(children: [
              Expanded(child: Text(details, style: muted)),
              _Action(key: const ValueKey('week-open'), icon: Lucide.squareArrowOutUpRight,
                words: 'Open thread'.t, color: _accent(t, TldrKind.circle), onPressed: () => widget.open(card)),
            ]),
          ),
      ]),
    );
  }

  Widget _part(BuildContext context, WeekChat chat, WeekBatch batch, bool compact) {
    final t = context.tokens;
    final open = batch == messages;
    final start = batch.lines.first.at, end = batch.lines.last.at;
    final time = [messageWhen(start, week.until), if (start != end) messageWhen(end, week.until)].join(' – ');
    final range = 'Source messages {start}–{end} of {n}'.tf({'start': batch.first + 1, 'end': batch.last + 1, 'n': chat.card.count});
    final muted = pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'));
    final ink = t.color('app-ink-2');
    final accent = _accent(t, TldrKind.circle);
    return Padding(
      padding: EdgeInsetsDirectional.only(start: compact ? 0 : 52),
      child: Container(
        padding: const EdgeInsets.only(top: 14, bottom: 8),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: t.color('app-rule')))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text([time, if (batch.desktop) 'From desktop'.t].join(' · '), style: muted),
          const SizedBox(height: 5),
          Text(batch.summary == null ? _fallback(batch) : ownWords(batch.summary!),
            style: pageText(t, t.fontSize('sm'), height: 1.5, color: batch.summary == null ? t.color('app-ink-3') : t.color('app-ink'))),
          Semantics(
            expanded: open,
            child: _Action(
              key: ObjectKey(batch),
              icon: open ? Lucide.chevronUp : Lucide.chevronDown,
              words: range, color: open ? accent : t.color('app-ink-3'),
              onPressed: () => setState(() => messages = open ? null : batch),
            ),
          ),
          if (open)
            Container(
              key: const ValueKey('week-messages'),
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsetsDirectional.only(start: 14),
              decoration: BoxDecoration(border: BorderDirectional(start: BorderSide(width: 2, color: t.color('app-rule')))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final m in batch.lines) ...[
                  Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text(m.mine ? 'You'.t : ownWords(m.who), style: muted.copyWith(fontWeight: FontWeight.w600, color: m.mine ? accent : ink)),
                    Text(messageWhen(m.at, week.until), style: muted),
                  ]),
                  const SizedBox(height: 3),
                  Text(ownWords(m.text), style: pageText(t, t.fontSize('sm'), color: ink, height: 1.45)),
                  const SizedBox(height: 10),
                ],
              ]),
            ),
        ]),
      ),
    );
  }
}
