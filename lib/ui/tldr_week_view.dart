part of 'tldr_dashboard.dart';

/// One source inspector for the selected conversation. Only visible rows and
/// the selected batch are built, even with thousands of messages in the week.
class _WeekView extends StatefulWidget {
  const _WeekView({required this.week, required this.back, required this.open});
  final TldrWeek week;
  final VoidCallback back;
  final ValueChanged<TldrCard> open;
  @override
  State<_WeekView> createState() => _WeekViewState();
}

class _WeekViewState extends State<_WeekView> {
  String? picked, source;
  TldrKind? kind;
  bool showGaps = false;
  int batch = 0;
  TldrWeek get week => widget.week;
  void _filter(BuildContext context) {
    void apply({String? network, TldrKind? type}) => setState(() {
      source = network;
      kind = type;
      picked = null;
      batch = 0;
    });
    showChoices(
      context,
      title: 'Conversations'.t,
      choices: [
        Choice('All conversations'.t, Lucide.listFilter, () => apply(), selected: source == null && kind == null),
        Choice('Direct messages'.t, Lucide.messageSquare, () => apply(type: TldrKind.dm), selected: kind == TldrKind.dm),
        Choice('Groups and channels'.t, Lucide.users, () => apply(type: TldrKind.chat), selected: kind == TldrKind.chat),
        for (final name in week.chats.map((c) => c.source).toSet())
          Choice(name, Lucide.messageSquare, () => apply(network: name), selected: name == source),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ColoredBox(
      color: t.color('glacier-bg'),
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 720;
            final pad = wide ? 24.0 : 12.0;
            return ListenableBuilder(
              listenable: week,
              builder: (context, _) {
                final enabled = Summaries.chosen(week.app);
                final rows = week.chats
                    .where((c) => source != null ? c.source == source : kind == null || (c.card.kind == TldrKind.dm) == (kind == TldrKind.dm))
                    .toList();
                final chat = rows.where((c) => c.card.key == picked).firstOrNull ?? (wide ? rows.firstOrNull : null);
                final count = rows.fold(0, (n, c) => n + c.card.count);
                final done = rows.fold(0, (n, c) => n + c.summarized);
                final accent = _accent(t, TldrKind.circle);
                final muted = pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'));
                final filter =
                    source ??
                    (kind == null
                        ? 'All conversations'.t
                        : kind == TldrKind.dm
                        ? 'Direct messages'.t
                        : 'Groups and channels'.t);
                final single = !wide && chat != null && !showGaps;
                final head = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _Action(
                          key: const ValueKey('week-back'),
                          icon: showGaps || single ? Lucide.arrowLeft : Lucide.x,
                          words: showGaps
                              ? 'Weekly catch-up'.t
                              : single
                              ? filter
                              : 'Close'.t,
                          onPressed: showGaps
                              ? () => setState(() => showGaps = false)
                              : single
                              ? () => setState(() => picked = null)
                              : widget.back,
                        ),
                        if (!showGaps && enabled)
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _Action(icon: Lucide.listFilter, words: filter, onPressed: () => _filter(context)),
                              _Action(
                                key: const ValueKey('week-retry'),
                                icon: week.running ? Lucide.square : Lucide.refreshCw,
                                words: week.running ? 'Stop'.t : 'Resummarize'.t,
                                color: accent,
                                onPressed: week.running
                                    ? week.stop
                                    : () {
                                        setState(() {
                                          batch = 0;
                                          picked = null;
                                          kind = null;
                                          source = null;
                                        });
                                        unawaited(week.scan(refresh: true));
                                      },
                              ),
                            ],
                          ),
                      ],
                    ),
                    if (!single) ...[
                      const SizedBox(height: 6),
                      Text(
                        showGaps ? 'Incomplete history'.t : 'Weekly catch-up'.t,
                        style: pageText(t, t.lenOf('1.625rem'), weight: 'bold', color: t.color('app-ink'), tracking: -.7),
                      ),
                      Text('${'Past 7 days'.t}  ·  ${messageWhen(week.from, week.until)} – ${messageWhen(week.until, week.from)}', style: muted),
                      const SizedBox(height: 12),
                      if (!showGaps && enabled) ...[
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Text(
                              week.collecting
                                  ? 'Reading history · {n} conversations checked'.tf({'n': week.checked})
                                  : '{done} of {all} messages summarized · {n} conversations'.tf({'done': done, 'all': count, 'n': rows.length}),
                              style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink')),
                            ),
                            if (week.model.isNotEmpty)
                              Row(
                                key: const ValueKey('week-model'),
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AppIcon(Lucide.brain, size: 16, color: accent, wash: false),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(week.model, style: muted.copyWith(color: accent)),
                                  ),
                                ],
                              ),
                          ],
                        ),
                        if (!week.collecting && count > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Container(
                              height: 4,
                              alignment: AlignmentDirectional.centerStart,
                              color: t.color('app-rule'),
                              child: FractionallySizedBox(
                                widthFactor: done / count,
                                child: ColoredBox(color: accent, child: const SizedBox.expand()),
                              ),
                            ),
                          ),
                        if (week.running && week.current.isNotEmpty)
                          Text(ownWords(week.current), maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                        if (week.stopped) Text('Stopped. Resummarize to check the full week.'.t, style: muted),
                        if (Qwen.instance.summaryFailure case final failure?)
                          Text(failure.t, style: muted.copyWith(color: _accent(t, TldrKind.chat)))
                        else if (week.unavailable && count > done)
                          Text('Local AI is unavailable. Matching desktop summaries and source messages are shown.'.t, style: muted),
                        if (week.gaps.isNotEmpty)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: _Action(
                              icon: Lucide.circleAlert,
                              words: 'Incomplete history · {n} sources'.tf({'n': week.gaps.length}),
                              color: _accent(t, TldrKind.chat),
                              onPressed: () => setState(() => showGaps = true),
                            ),
                          ),
                      ],
                    ],
                    const SizedBox(height: 12),
                  ],
                );
                final list = ListView.builder(
                  key: ValueKey(('week-list', filter)),
                  primary: false,
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final c = rows[i];
                    final selected = c == chat;
                    return GlacierPressable(
                      key: ValueKey('week-row-${c.card.key}'),
                      onPressed: () => setState(() {
                        picked = c.card.key;
                        batch = 0;
                      }),
                      semanticLabel: c.card.title,
                      selected: selected,
                      builder: (context, state) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                        decoration: BoxDecoration(
                          color: selected
                              ? accent.withValues(alpha: .14)
                              : state.hovered || state.focused
                              ? accent.withValues(alpha: .07)
                              : null,
                          border: Border(
                            bottom: BorderSide(color: t.color('app-rule')),
                            left: BorderSide(width: 3, color: selected ? accent : const Color(0x00000000)),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                if (c.card.network case final n?)
                                  inboxMark(n, size: 16, badge: true)
                                else
                                  AppIcon(Lucide.messageSquare, size: 16, color: accent, wash: false),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    ownWords(c.card.title),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink')),
                                  ),
                                ),
                                if (!wide) AppIcon(Lucide.chevronRight, size: 16, color: t.color('app-ink-3'), wash: false),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text('${c.source} · ${ownWords(c.location)}', style: muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                            Text(
                              [
                                if (!week.collecting && c.summarized != c.card.count)
                                  '{done} of {n} summarized'.tf({'done': c.summarized, 'n': c.card.count})
                                else
                                  _messages(c.card.count),
                                listWhen(c.card.last, week.until),
                              ].join(' · '),
                              style: muted,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
                final detail = chat == null ? null : _detail(context, chat);
                Widget body;
                if (!enabled) {
                  body = Center(child: Text('Turn on summaries in Settings → Messages → Summaries.'.t, style: muted));
                } else if (showGaps) {
                  final gaps = week.gaps.toList();
                  body = ListView.builder(
                    itemCount: gaps.length + 1,
                    itemBuilder: (context, i) => Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(
                        i == 0 ? 'Some sources could not return their full history. Resummarize to retry.'.t : ownWords(gaps[i - 1]),
                        style: muted,
                      ),
                    ),
                  );
                } else if (rows.isEmpty) {
                  body = Center(
                    child: Text(week.collecting ? 'Checking connected accounts…'.t : 'No messages found for this selection.'.t, style: muted),
                  );
                } else if (wide) {
                  body = Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 36, child: list),
                      Container(width: 1, color: t.color('app-rule')),
                      Expanded(flex: 64, child: detail!),
                    ],
                  );
                } else {
                  body = detail ?? list;
                }
                return Padding(
                  padding: EdgeInsets.all(pad),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1200),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: math.max(48, box.maxHeight * .49)),
                            child: SingleChildScrollView(primary: false, child: head),
                          ),
                          Expanded(
                            child: Container(
                              clipBehavior: Clip.antiAlias,
                              decoration: BoxDecoration(
                                border: Border.all(color: t.color('app-rule')),
                                borderRadius: BorderRadius.circular(12),
                                color: t.color('app-paper-2'),
                              ),
                              child: body,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _detail(BuildContext context, WeekChat chat) {
    final t = context.tokens;
    final card = chat.card;
    final index = batch.clamp(0, chat.batches.length - 1);
    final b = chat.batches[index];
    final text = b.summary;
    final grey = pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'));
    final ink = t.color('app-ink');
    final accent = _accent(t, TldrKind.circle);
    final a = b.lines.first.at, z = b.lines.last.at;
    final authors = {
      for (final m in b.lines)
        if (m.who.isNotEmpty) m.mine ? 'You'.t : ownWords(m.who),
    };
    final range = [messageWhen(a, week.until), if (a != z) messageWhen(z, week.until)].join(' – ');
    return ListView(
      key: ValueKey((card.key, index)),
      primary: false,
      padding: const EdgeInsets.all(18),
      children: [
        Text([chat.source, ownWords(chat.location)].join(' / '), style: grey.copyWith(color: accent)),
        const SizedBox(height: 6),
        Text(
          ownWords(card.title),
          style: pageText(t, t.fontSize('lg'), weight: 'bold', color: ink),
        ),
        if (chat.batches.length > 1)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconTap(
                key: const ValueKey('week-prev'),
                icon: Lucide.chevronLeft,
                label: 'Previous summary'.t,
                onPressed: index > 0 ? () => setState(() => batch = index - 1) : null,
              ),
              Text('Part {i} of {n}'.tf({'i': index + 1, 'n': chat.batches.length}), style: grey),
              IconTap(
                key: const ValueKey('week-next'),
                icon: Lucide.chevronRight,
                label: 'Next summary'.t,
                onPressed: index < chat.batches.length - 1 ? () => setState(() => batch = index + 1) : null,
              ),
            ],
          ),
        const SizedBox(height: 10),
        Text(
          text != null
              ? ownWords(text)
              : b.attempted
              ? 'No AI summary for these messages.'.t
              : week.running
              ? 'Waiting for summary…'.t
              : 'Not summarized'.t,
          key: const ValueKey('week-summary'),
          style: pageText(t, t.lenOf('1rem'), weight: 'medium', height: 1.4, color: text == null ? t.color('app-ink-3') : ink),
        ),
        const SizedBox(height: 10),
        Text([if (b.desktop) 'From desktop'.t, range, if (authors.isNotEmpty) authors.join(', ')].join(' · '), style: grey),
        const SizedBox(height: 14),
        Container(height: 1, color: t.color('app-rule')),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Source messages {start}–{end} of {n}'.tf({'start': b.first + 1, 'end': b.last + 1, 'n': card.count}),
              style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink),
            ),
            _Action(icon: Lucide.squareArrowOutUpRight, words: 'Open thread'.t, color: accent, onPressed: () => widget.open(card)),
          ],
        ),
        for (final m in b.lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Avatar(
                  people: [Person(address: m.who, name: m.mine ? 'You'.t : m.who)],
                  size: 30,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            m.mine ? 'You'.t : ownWords(m.who),
                            style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: m.mine ? accent : ink),
                          ),
                          Text(messageWhen(m.at, week.until), style: grey),
                        ],
                      ),
                      Text(ownWords(m.text), style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.45)),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
