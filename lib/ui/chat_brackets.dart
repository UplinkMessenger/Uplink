part of 'chat_rail.dart';

/// Read actual row positions at paint time. No work proportional to the
/// history during scrolling, and no row widgets just to draw the brackets.
class _Brackets extends StatelessWidget {
  const _Brackets({required this.rows, required this.lead, required this.sections, required this.colors, required this.folded,
    required this.linked, required this.onToggle, required this.moves, required this.preview, required this.shown});

  final RenderChatRows rows;
  final int lead;
  final List<ChatSection?> sections;
  final Map<int, Color> colors;
  final Set<int> folded;
  final ValueNotifier<ChatSection?> linked;
  final ValueChanged<ChatSection> onToggle;
  final Listenable moves;
  final ValueListenable<({int mark, double y})?> preview;
  final Animation<double> shown;

  @override
  Widget build(BuildContext context) {
    final painter = _BracketPainter(this, context.tokens.color('app-paper'));
    // The underlying list still receives the down event and can win a
    // vertical drag. Only a completed tap changes the fold.
    return MouseRegion(
      opaque: false,
      onHover: (e) => linked.value = painter.at(e.localPosition.dy),
      onExit: (_) => linked.value = null,
      child: GestureDetector(
        key: const ValueKey('chat-brackets'),
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true, // Each section also has a labelled control in Topics.
        onTapUp: (d) {
          final section = painter.at(d.localPosition.dy);
          if (section != null) onToggle(section);
        },
        child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: painter))),
      ),
    );
  }
}

class _BracketPainter extends CustomPainter {
  _BracketPainter(this.source, this.paper) : super(repaint: source.moves);

  final _Brackets source;
  final Color paper;
  final _hits = <({ChatSection section, double top, double bottom})>[];

  ChatSection? at(double y) => _hits.where((span) => span.top <= y && y < span.bottom).firstOrNull?.section;

  @override
  void paint(Canvas canvas, Size size) {
    _hits.clear();
    final rows = source.rows;
    final view = rows.view;
    if (!rows.attached || view == null || size.isEmpty) return;
    canvas.clipRect(Offset.zero & size);
    final mark = source.preview.value?.mark;
    final active = source.linked.value ?? (!source.shown.isDismissed && mark != null && mark < source.sections.length ? source.sections[mark] : null);
    final x = size.width / 2;
    final limit = math.min(source.sections.length, view.hi.ceil() - source.lead);
    for (int i = math.max(0, view.lo.floor() - source.lead); i < limit;) {
      final section = source.sections[i];
      if (section == null) break;
      i = section.oldest + 1;
      if (section.count < 2 || i + source.lead > rows.heights.length) continue;
      double y(int row) => size.height + rows.scrolled - rows.heights.before(row + source.lead);
      final closed = source.folded.contains(section.oldest);
      final top = y(i), bottom = y(closed ? section.oldest : section.newest);
      final start = math.max(top, 0.0), end = math.min(bottom, size.height);
      if (end <= start) continue;
      final color = source.colors[section.oldest]!;
      final hot = section == active;
      final pen = Paint()
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke
        ..strokeWidth = hot ? 2 : 1.35
        ..color = color.withValues(alpha: hot ? 1 : .68);
      final path = Path()..moveTo(x - 9, top + 4)..quadraticBezierTo(x, top + 4, x, top + 12)
        ..lineTo(x, bottom - 12)..quadraticBezierTo(x, bottom - 4, x - 9, bottom - 4);
      canvas.drawPath(path, pen);
      if (end - start < 36) continue;
      _hits.add((section: section, top: start, bottom: end));
      // Keep the handle in reach, including midway through a tall exchange.
      final center = Offset(x, ((top + bottom) * .5).clamp(start + 18, end - 18));
      final box = RRect.fromRectAndRadius(Rect.fromCenter(center: center, width: 23, height: 23), const Radius.circular(7));
      canvas.drawRRect(box.inflate(3), Paint()..color = paper);
      if (hot) canvas.drawRRect(box, Paint()..color = color);
      canvas.drawRRect(box, pen..color = color);
      pen..color = hot ? paper : color..strokeWidth = 1.8;
      canvas.drawLine(center - const Offset(5, 0), center + const Offset(5, 0), pen);
      if (closed) canvas.drawLine(center - const Offset(0, 5), center + const Offset(0, 5), pen);
    }
  }

  @override
  bool shouldRepaint(_BracketPainter old) => true;
}

/// The header placement keeps the same groups and fold state, freeing a
/// column of text. Follow the visible exchange when it leaves the strip.
class _TopicStrip extends StatefulWidget {
  const _TopicStrip({required this.sections, required this.ticks, required this.colors, required this.senders, required this.folded,
    required this.linked, required this.rows, required this.lead, required this.onJump});

  final List<ChatSection> sections;
  final List<RailTick> ticks;
  final Map<int, Color> colors;
  final Map<String, Color> senders;
  final Set<int> folded;
  final ValueNotifier<ChatSection?> linked;
  final RenderChatRows? rows;
  final int lead;
  final ValueChanged<ChatSection> onJump;

  @override
  State<_TopicStrip> createState() => _TopicStripState();
}

class _TopicStripState extends State<_TopicStrip> {
  final _scroll = ScrollController();
  static const _extent = 48.0;
  bool _scheduled = false;
  (int, int)? _visible;

  @override
  void initState() {
    super.initState();
    widget.rows?.laid.addListener(_follow);
    _follow();
  }

  @override
  void didUpdateWidget(_TopicStrip old) {
    super.didUpdateWidget(old);
    if (old.rows != widget.rows) {
      old.rows?.laid.removeListener(_follow);
      widget.rows?.laid.addListener(_follow);
    }
    if (widget.sections != old.sections || widget.lead != old.lead || old.rows != widget.rows) {
      _visible = null;
      _follow();
    }
  }

  @override
  void dispose() {
    widget.rows?.laid.removeListener(_follow);
    _scroll.dispose();
    super.dispose();
  }

  void _follow() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !_scroll.hasClients) return;
      final seen = widget.rows?.view;
      if (seen == null) return;
      final range = (seen.lo.floor() - widget.lead, seen.hi.ceil() - widget.lead);
      if (range == _visible) return;
      setState(() => _visible = range);
      final middle = (range.$1 + range.$2) ~/ 2;
      final sections = widget.sections;
      var lo = 0, hi = sections.length - 1;
      while (lo < hi) {
        final mid = (lo + hi) ~/ 2;
        if (sections[mid].newest > middle) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      final at = (sections.length - 1 - lo) * _extent;
      final p = _scroll.position;
      if (at < p.pixels || at + _extent > p.pixels + p.viewportDimension) {
        _scroll.jumpTo((at - (p.viewportDimension - _extent) / 2).clamp(0.0, p.maxScrollExtent));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Directionality(textDirection: TextDirection.ltr, child: ListView.builder(
      key: const ValueKey('chat-map-strip'),
      reverse: true,
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      itemExtent: _extent,
      itemCount: widget.sections.length,
      itemBuilder: (context, i) {
        final s = widget.sections[widget.sections.length - 1 - i];
        final color = widget.colors[s.oldest]!;
        final folded = widget.folded.contains(s.oldest);
        final seen = _visible != null && s.oldest >= _visible!.$1 && s.newest < _visible!.$2;
        final count = folded ? 3 : math.min(6, s.oldest - s.newest + 1);
        return MouseRegion(
          onEnter: (_) => widget.linked.value = s,
          onExit: (_) => widget.linked.value = null,
          child: GlacierPressable(
            key: ValueKey('chat-map-jump-${s.oldest}'),
            semanticLabel: '${"Jump to section".t}, ${_messageCount(s.count)}',
            onPressed: () => widget.onJump(s),
            builder: (context, state) {
              final hot = state.hovered || state.focused;
              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: hot ? .21 : seen ? .12 : .04),
                  border: Border.all(color: color.withValues(alpha: hot ? 1 : seen ? .48 : .16)),
                  borderRadius: BorderRadius.circular(9),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (var j = 0; j < count; j++)
                    Builder(builder: (_) {
                      final tick = widget.ticks[s.oldest - j * (s.oldest - s.newest) ~/ math.max(1, count - 1)];
                      final ink = folded ? color : tick.mine ? t.color('app-accent') : widget.senders[tick.who] ?? t.color('app-ink-2');
                      return Align(
                        alignment: folded ? Alignment.center : tick.mine ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          height: 3, width: folded ? 21.0 - j * 6 : (9 + 11 * tick.rate) * (hot ? 1.25 : 1),
                          margin: const EdgeInsets.symmetric(vertical: 1.5),
                          decoration: BoxDecoration(color: ink.withValues(alpha: seen || hot ? 1 : .64), borderRadius: BorderRadius.circular(2)),
                        ),
                      );
                    }),
                ]),
              );
            },
          ),
        );
      },
    ));
  }
}
