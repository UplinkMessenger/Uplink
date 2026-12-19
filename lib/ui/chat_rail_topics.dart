part of 'chat_rail.dart';

/// Keep the label visible at rest. The outline and the scrubber have
/// separate touch targets, so opening Topics never moves the conversation.
class _TopicButton extends StatelessWidget {
  const _TopicButton({required this.open, required this.count, required this.onOpen, required this.panel});

  final bool open;
  final int count;
  final ValueChanged<bool> onOpen;
  final Widget panel;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final width = MediaQuery.sizeOf(context).width;
    return GlacierPopover(
      open: open,
      onOpenChange: onOpen,
      placement: width < 460 ? Placement.bottomEnd : Placement.leftStart,
      ariaLabel: 'Chat topics'.t,
      minWidth: 0,
      maxWidth: math.min(376, width - 20),
      padding: EdgeInsets.zero,
      showArrow: false,
      trigger: (context, trigger) => GlacierPressable(
        key: const ValueKey('chat-rail-topics'),
        onPressed: trigger.toggle,
        semanticLabel: count == 0 ? 'Chat topics'.t : 'Chat topics, {n} collapsed'.tf({'n': '$count'}),
        builder: (context, state) {
          final ink = t.color(open ? 'app-on-accent' : 'app-ink');
          return ExcludeSemantics(child: Container(
            width: 44,
            height: 46,
            decoration: BoxDecoration(
              color: t.color(open ? 'app-accent' : state.hovered || state.pressed ? 'app-paper-3' : 'app-paper-2'),
              border: Border.all(color: ink.withValues(alpha: state.focused ? .85 : .14)),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                AppIcon(Lucide.listTree, size: 17, color: ink, wash: false),
                if (count > 0) const SizedBox(width: 3),
                if (count > 0)
                  Flexible(child: Text('$count', maxLines: 1, style: pageText(t, 11, weight: 'bold', color: ink))),
              ]),
              const SizedBox(height: 2),
              Flexible(child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: FittedBox(fit: BoxFit.scaleDown, child: Text('Topics'.t, style: pageText(t, 11, weight: 'semibold', color: ink))),
              )),
            ]),
          ));
        },
      ),
      child: panel,
    );
  }
}

String _messageCount(int count) => count == 1 ? '1 message'.t : '{n} messages'.tf({'n': '$count'});

/// A single action shared by the outline and the scrub preview. The label
/// stays in place when toggled, including when several topics are folded.
class _FoldButton extends StatelessWidget {
  const _FoldButton({super.key, required this.collapsed, required this.onPressed, this.count});

  final bool collapsed;
  final int? count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final label = count == null ? 'Expand all'.t : collapsed ? 'Expand'.t : 'Collapse'.t;
    final ink = t.color('app-ink');
    return GlacierPressable(
      semanticLabel: count == null ? label : '$label ${_messageCount(count!)}',
      onPressed: onPressed,
      builder: (context, state) => ExcludeSemantics(child: SizedBox(
        height: 44,
        width: 92,
        child: Center(child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: ink.withValues(alpha: state.hovered || state.pressed ? .16 : collapsed ? .11 : .065),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: ink.withValues(alpha: state.focused ? .8 : .08)),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (count != null) ...[
              AppIcon(collapsed ? Lucide.chevronsUpDown : Lucide.chevronsDownUp, size: 15, wash: false, color: ink),
              const SizedBox(width: 4),
            ],
            Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: pageText(t, 12, weight: 'semibold', color: ink)))),
          ]),
        )),
      )),
    );
  }
}

class _TopicList extends StatefulWidget {
  const _TopicList({required this.sections, required this.marks, required this.summaries, required this.colors, required this.saved, required this.collapsed,
    required this.header, required this.onPlace,
    required this.current, required this.onJump, required this.onToggle, required this.onExpandAll, required this.onClose});

  final List<ChatSection> sections;
  final List<RailMark> marks;
  final Map<int, RailTopic> summaries;
  final Map<int, Color> colors;
  final bool header;
  final ValueChanged<bool> onPlace;
  final Set<int> saved;
  final Map<Object, List<Object>> collapsed;
  final ChatSection? Function() current;
  final ValueChanged<ChatSection> onJump, onToggle;
  final VoidCallback onExpandAll, onClose;

  @override
  State<_TopicList> createState() => _TopicListState();
}

class _TopicListState extends State<_TopicList> {
  ScrollController? _scroll;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color('app-ink');
    final secondary = t.color('app-ink-2');
    final active = widget.current();
    final media = MediaQuery.of(context);
    final height = (media.size.height - media.viewInsets.bottom - 92).clamp(144.0, 484.0);
    final extent = math.max(76.0, media.textScaler.scale(52) + 22);
    if (_scroll == null) {
      final index = active == null ? -1 : widget.sections.indexOf(active);
      final fromEnd = index < 0 ? 0 : widget.sections.length - 1 - index;
      final visible = math.max(1, ((height - 96) / extent).floor());
      _scroll = ScrollController(initialScrollOffset: math.max(0, fromEnd - visible ~/ 2) * extent, keepScrollOffset: false);
    }
    return Container(
      constraints: BoxConstraints(maxHeight: height),
      decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg'))),
      padding: const EdgeInsets.fromLTRB(6, 2, 6, 6),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          const SizedBox(width: 10),
          Expanded(child: Text('Chat topics'.t, overflow: TextOverflow.ellipsis, maxLines: 1, style: pageText(t, 16, weight: 'bold', color: ink))),
          if (widget.collapsed.isNotEmpty) _FoldButton(collapsed: true, onPressed: widget.onExpandAll),
          IconTap(label: 'Close', icon: Lucide.x, size: 18, box: 44, onPressed: widget.onClose),
        ]),
        if (height >= 180)
          Row(children: [
            for (final header in [false, true])
              Expanded(child: GlacierPressable(
                key: ValueKey(header ? 'chat-map-header' : 'chat-map-right'),
                onPressed: () => widget.onPlace(header),
                semanticLabel: header ? 'Header'.t : 'Top right'.t,
                builder: (context, state) => Container(
                  height: 36,
                  margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: ink.withValues(alpha: widget.header == header ? .14 : state.hovered ? .08 : .035),
                    border: Border.all(color: ink.withValues(alpha: state.focused ? .85 : .08)),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: FittedBox(fit: BoxFit.scaleDown, child: Row(children: [
                    if (widget.header == header) AppIcon(Lucide.check, size: 14, color: ink, wash: false),
                    if (widget.header == header) const SizedBox(width: 6),
                    Text(header ? 'Header'.t : 'Top right'.t, style: pageText(t, 13, weight: 'semibold', color: widget.header == header ? ink : secondary)),
                  ])),
                ),
              )),
          ]),
        Flexible(child: ListView.builder(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          controller: _scroll,
          reverse: true,
          itemExtent: extent,
          itemCount: widget.sections.length,
          itemBuilder: (context, index) {
            final s = widget.sections[widget.sections.length - 1 - index];
            final first = widget.marks[s.oldest];
            final summary = widget.summaries[s.oldest];
            final folded = widget.collapsed.containsKey(first.identity);
            final title = summary?.label ?? '${first.author}: ${first.excerpt}';
            final when = messageWhen(DateTime.fromMillisecondsSinceEpoch(first.at));
            final details = '${_messageCount(s.count)}  ·  $when';
            final color = widget.colors[s.oldest]!;
            return Container(
              margin: const EdgeInsets.symmetric(vertical: 2),
              padding: const EdgeInsetsDirectional.only(end: 6),
              decoration: BoxDecoration(
                color: s == active ? ink.withValues(alpha: .06) : null,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Row(children: [
                Expanded(child: GlacierPressable(
                  semanticLabel: 'Jump to section'.t,
                  onPressed: () => widget.onJump(s),
                  builder: (context, state) => Container(
                    padding: const EdgeInsetsDirectional.fromSTEB(10, 4, 8, 4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      color: state.hovered || state.focused || state.pressed ? ink.withValues(alpha: .1) : null,
                    ),
                    child: Row(children: [
                      Container(
                        width: 3,
                        height: folded ? 12 : 40,
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: s == active ? 1 : .8),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Flexible(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, 13.5, height: 1.25, color: folded ? secondary : ink, weight: 'semibold'))),
                        const SizedBox(height: 4),
                        Row(children: [
                          if (widget.saved.contains(s.oldest)) ...[
                            AppIcon(Lucide.bookmarkCheck, size: 13, wash: false, color: secondary, semanticLabel: 'Bookmarked'.t),
                            const SizedBox(width: 4),
                          ],
                          if (summary != null) ...[
                            AppIcon(Lucide.sparkles, size: 12, wash: false, color: secondary, semanticLabel: 'On-device summary'.t),
                            const SizedBox(width: 4),
                          ],
                          Expanded(child: Text(details, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, 11.5, color: secondary))),
                        ]),
                      ])),
                    ]),
                  ),
                )),
                if (s.count > 1)
                  _FoldButton(key: ValueKey('chat-topic-toggle-${first.identity}'), count: s.count, collapsed: folded, onPressed: () => widget.onToggle(s)),
              ]),
            );
          },
        )),
      ]),
    );
  }
}

/// The whole row reopens the exchange, including the count and the excerpt.
class _FoldedExchange extends StatelessWidget {
  const _FoldedExchange({super.key, required this.opening, required this.count, required this.summary, required this.onExpand});

  final RailMark opening;
  final int count;
  final String? summary;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color('app-ink');
    final secondary = t.color('app-ink-2');
    final title = summary ?? '${opening.author}: ${opening.excerpt}';
    final when = messageWhen(DateTime.fromMillisecondsSinceEpoch(opening.at));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: GlacierPressable(
        onPressed: onExpand,
        semanticLabel: 'Expand topic'.t,
        builder: (context, state) => Container(
          constraints: const BoxConstraints(minHeight: 56),
          decoration: BoxDecoration(
            color: t.color(state.hovered || state.pressed ? 'app-paper-3' : 'app-paper-2'),
            border: Border.all(color: ink.withValues(alpha: state.focused ? .85 : .14)),
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(children: [
            AppIcon(Directionality.of(context) == TextDirection.rtl ? Lucide.chevronLeft : Lucide.chevronRight, size: 18, color: ink, wash: false),
            const SizedBox(width: 8),
            Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, 13.5, weight: 'semibold', color: ink, height: 1.25)),
              const SizedBox(height: 3),
              Text('${_messageCount(count)}  ·  $when', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, 11.5, color: secondary)),
            ])),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 72),
              child: FittedBox(fit: BoxFit.scaleDown, child: Text('Expand'.t, style: pageText(t, 12, weight: 'semibold', color: ink))),
            ),
          ]),
        ),
      ),
    );
  }
}
