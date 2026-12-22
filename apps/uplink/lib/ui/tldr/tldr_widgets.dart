part of 'tldr_dashboard.dart';

/// The editor covers exactly the heading, leaving the content in place.
class _Panel extends StatelessWidget {
  const _Panel({required this.id, required this.child, this.count, this.trailing});
  final TldrWidget id;
  final Widget child;
  final int? count;
  final Widget Function(bool compact)? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final slot = _WidgetStyle.of(context);
    final ink = t.color('app-ink');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DrawnFor(
        of: [t, slot.title, slot.options, id, count, trailing],
        builder: (_) => Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 10, 0),
          child: SizedBox(height: 44, child: LayoutBuilder(builder: (context, box) => Row(children: [
            AppIcon(id.icon, size: 18, wash: false, color: slot.options.tone == WidgetTone.auto ? t.color('app-ink-3') : slot.options.ink(t)),
            const SizedBox(width: 7),
            Expanded(child: Row(children: [
              Flexible(child: Semantics(header: true, child: Text(slot.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: pageText(t, t.fontSize('sm') + 1, weight: 'semibold', color: ink, tracking: -.3)))),
              if (count != null) ...[
                const SizedBox(width: 7),
                Text('$count', style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: _accent(t, TldrKind.circle))),
              ],
            ])),
            ?trailing?.call(box.maxWidth < MediaQuery.textScalerOf(context).scale(240)),
          ]))),
        ),
      ),
      Expanded(child: child),
      const SizedBox(height: 8),
    ]);
  }
}

class _Quiet extends StatelessWidget {
  const _Quiet({required this.icon, required this.words});
  final LucideIcon icon;
  final String words;

  @override
  Widget build(BuildContext context) => DrawnFor(of: [icon, words], builder: _empty);

  Widget _empty(BuildContext context) {
    final t = context.tokens;
    final muted = t.color('app-ink-3');
    return Center(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIcon(icon, size: 23, wash: false, color: muted),
        const SizedBox(height: 8),
        Flexible(child: Text(words, textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis,
            style: pageText(t, t.fontSize('sm'), color: muted))),
      ],
    )));
  }
}

class _Metrics extends StatelessWidget {
  const _Metrics({required this.cards, required this.source, required this.onChanged, required this.scope});
  final TldrScope? scope;
  final List<TldrCard> cards;
  final TldrKind? source;
  final ValueChanged<TldrKind?> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final totals = [for (final kind in TldrKind.values) cards.where((c) => c.kind == kind).toList()];
    final counts = totals.map(_missed).toList();
    final colors = [for (final kind in TldrKind.values) _accent(t, kind)];
    final sum = _missed(cards);
    final muted = t.color('app-ink-3');
    return _Panel(id: TldrWidget.unread, child: LayoutBuilder(builder: (context, box) {
      final size = math.min(math.min(box.maxWidth * .40, box.maxHeight - 20), 150.0);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          if (size >= 76) ...[
            CustomPaint(
              painter: _UnreadRing(colors, counts, t.color('app-ink').withValues(alpha: .12)),
              child: SizedBox.square(dimension: size, child: Center(child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('$sum', style: pageText(t, (size * .26).clamp(20, 34), weight: 'bold', color: t.color('app-ink'))),
                  if (size > 112) Text('Unread'.t, style: pageText(t, t.fontSize('xs'), color: muted)),
                ]),
              ))),
            ).controlMotion(context, ControlEffect.metrics, value: (sum, counts[0], counts[1]), onInsert: true),
            const SizedBox(width: 9),
          ],
          Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (final kind in [
              if (scope == null) TldrKind.circle,
              if (scope?.hasDms ?? true) TldrKind.dm,
              TldrKind.chat,
            ])
              Flexible(child: _Metric(
                kind: kind, count: _total(totals[kind.index]), missed: counts[kind.index], active: source == kind,
                scope: scope, onChanged: onChanged,
              )),
          ])),
        ]),
      );
    }));
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.kind, required this.count, required this.missed, required this.active, required this.onChanged, required this.scope});
  final TldrScope? scope;
  final TldrKind kind;
  final int count, missed;
  final bool active;
  final ValueChanged<TldrKind?> onChanged;

  @override
  Widget build(BuildContext context) => DrawnFor(
    of: [kind, count, missed, active, scope, onChanged],
    builder: _button,
  );

  Widget _button(BuildContext context) {
    final t = context.tokens;
    final name = switch (kind) {
      TldrKind.circle => 'Circles'.t,
      TldrKind.dm => 'DMs'.t,
      TldrKind.chat => scope == null ? 'Chats'.t : scope!.isCircle ? 'Spaces'.t : 'Channels'.t,
    };
    final accent = _accent(t, kind);
    final said = '{n} missed'.tf({'n': missed});
    return GlacierPressable(
      key: ValueKey('tldr-tile-${kind.name}'), onPressed: () => onChanged(active ? null : kind),
      toggled: active, semanticLabel: '$name, $said, ${_messages(count)}',
      builder: (context, state) => Container(
        height: 40 + 2 * _WidgetStyle.of(context).options.spacing, padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          color: active ? accent.withValues(alpha: .14) : state.hovered || state.pressed ? t.color('app-paper-3') : null,
          border: state.focused ? Border.all(color: accent) : null,
        ),
        child: ExcludeSemantics(child: Row(children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: accent)),
          const SizedBox(width: 6),
          Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'),
                weight: 'medium', color: active ? accent : t.color('app-ink')))),
            Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: Text.rich(TextSpan(children: [
              TextSpan(text: said, style: TextStyle(fontWeight: FontWeight.w600, color: accent)),
              TextSpan(text: ' ${'of {n}'.tf({'n': count})}'),
            ]), style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))))),
          ])),
        ])),
      ),
    );
  }
}

class _UnreadRing extends CustomPainter {
  const _UnreadRing(this.colors, this.counts, this.track);
  final List<Color> colors;
  final List<int> counts;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint()..style = PaintingStyle.stroke..strokeWidth = size.width * .09;
    final rect = (Offset.zero & size).deflate(brush.strokeWidth / 2);
    final sum = counts.fold(0, (n, c) => n + c);
    if (sum == 0) {
      canvas.drawOval(rect, brush..color = track);
      return;
    }
    var start = -math.pi / 2;
    for (final (i, n) in counts.indexed) {
      final sweep = 2 * math.pi * n / sum;
      final gap = n == sum ? 0.0 : math.min(.05, sweep * .15);
      canvas.drawArc(rect, start, sweep - gap, false, brush..color = colors[i]);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_UnreadRing old) => track != old.track || !listEquals(counts, old.counts) || !listEquals(colors, old.colors);
}

class _ConversationList extends StatelessWidget {
  const _ConversationList({required this.id, required this.cards, required this.onPick});
  final TldrWidget id;
  final List<TldrCard> cards;
  final ValueChanged<TldrCard> onPick;

  @override
  Widget build(BuildContext context) {
    final list = cards.where((c) => switch (id) {
      TldrWidget.dms => c.kind == TldrKind.dm,
      TldrWidget.circles => c.kind == TldrKind.circle,
      TldrWidget.chats => c.kind == TldrKind.chat,
      TldrWidget.missed => c.missed,
      _ => true,
    }).toList();
    if (id != TldrWidget.missed) list.sort((a, b) => b.last.compareTo(a.last));
    // A room update doesn't change the direct messages beside it. Retain
    // their rows and focus while the visible immutable cards are unchanged.
    return DrawnFor(of: [id, onPick, Words.instance.language, ...list], builder: (context) => _panel(context, list));
  }

  Widget _panel(BuildContext context, List<TldrCard> list) {
    final t = context.tokens;
    final accent = _accent(t, TldrKind.circle);
    final muted = t.color('app-ink-3');
    return _Panel(id: id, child: list.isEmpty
        ? _Quiet(icon: id.icon, words: id == TldrWidget.missed ? 'Nothing missed'.t : 'No recent conversations'.t)
        : ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            primary: false, itemCount: list.length,
            itemBuilder: (context, i) {
              final card = list[i];
              final line = card.replyLines.last;
              final text = line.mine || card.kind != TldrKind.dm ? _line(line) : line.text;
              return GlacierPressable(
                key: ValueKey('tldr-${id.name}-${card.key}'),
                onPressed: () => onPick(card),
                semanticLabel: '${card.title}, $text',
                builder: (context, state) => Container(
                  decoration: BoxDecoration(
                    color: state.hovered || state.pressed || state.focused ? t.color('app-paper-3') : null,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  padding: EdgeInsets.symmetric(horizontal: 7, vertical: 3 + _WidgetStyle.of(context).options.spacing),
                  child: Row(children: [
                    _Face(card: card, size: 33),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(ownWords(card.title), maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink'))),
                      const SizedBox(height: 3),
                      Text(ownWords(text), maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: pageText(t, t.fontSize('xs'), color: muted)),
                    ])),
                    if (card.missed) ...[
                      const SizedBox(width: 5),
                      UnreadBadge(count: card.unread, compact: true, mentioned: card.mentioned, ink: accent, color: accent.withValues(alpha: .12)),
                    ],
                  ]),
                ),
              );
            },
          ));
  }
}

class _Upcoming extends StatelessWidget {
  const _Upcoming({required this.day});
  final TldrDay day;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(listenable: Scheduled.instance, builder: (context, _) {
      final options = _WidgetStyle.of(context).options;
      final messages = Scheduled.instance.all.where(day.includes).where((m) =>
        (options.sources.isEmpty || options.sources.contains(_scheduleSource(m))) &&
        (options.hours == 0 || !m.when.isAfter(day.now.add(Duration(hours:options.hours))))).toList();
      if (messages.isEmpty) {
        final words = 'No scheduled messages'.t;
        return DrawnFor(
          of: [words],
          builder: (_) => _Panel(id: TldrWidget.upcoming, child: _Quiet(icon: Lucide.calendarDays, words: words)),
        );
      }
      return _Panel(
        id: TldrWidget.upcoming,
        child: ListView.builder(
            primary: false, padding: const EdgeInsets.symmetric(horizontal: 10), itemCount: messages.length,
            itemBuilder: (context, i) {
              final message = messages[i];
              final when = message.stuck ? 'Not sent'.t : scheduleWhen(message.when);
              final title = message.who.isEmpty ? 'Scheduled message'.t : message.who;
              return GlacierPressable(
                key: ValueKey('tldr-upcoming-${message.id}'),
                semanticLabel: '$when, $title',
                onPressed: () => showScheduledMessage(context, message),
                builder: (context, state) => Container(
                  color: state.hovered || state.pressed || state.focused ? t.color('app-paper-3') : null,
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: options.spacing + 2),
                  child: Container(
                    padding: const EdgeInsetsDirectional.only(start: 10),
                    decoration: BoxDecoration(border: BorderDirectional(start: BorderSide(width: 3,
                        color: message.stuck ? t.danger : _accent(t, TldrKind.values[i % 3])))),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(when, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                      const SizedBox(height: 3),
                      Text(ownWords(title), maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink'))),
                    ]),
                  ),
                ),
              );
            },
          ));
    });
  }
}
